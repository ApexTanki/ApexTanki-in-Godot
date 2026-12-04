class_name BattleScoreboardTable
extends PanelContainer
## One table inside the hold-Tab scoreboard (docs/BATTLE_HUD_SPEC.md §2 "Hold Tab").
##
## A caption in the table's own colour ("RED TEAM (3)") with the team's score at its right, the
## column header and one [BattleScoreboardRow] per player, **sorted by Destroyed, highest first**.
## In deathmatch the scoreboard uses a single table with [constant TEAM_ALL]: the neutral green of
## the reference table, the caption "Players (8)" and no team score, because there are no teams to
## score.
##
## The team's score is the round's own (objectives fix pass, research objectives.md §3.3 C10):
## [method set_team_score] with `battle.round.state`'s `redScore` / `blueScore` — enemy kills in TDM
## (TankKillModel.java:261-279), captured flags in CTF, points in CP — the numbers the bottom-right score field shows.
## Before the battle screen has a round state it falls back to the sum of the players' kills. The caption row that would
## print it stays hidden (scoreboard_table.tscn): the reference's Tab table has no team score at all
## (client-main TableStatistics.as / ViewStatistics.as draw the name plate and the player rows only), so the
## score is carried for the data and the tools, and drawn by the score field alone.
##
## The rows are re-bound on every [method set_players]: the row nodes are kept and only added or removed when the
## player count changes (perf pass, research perf.md C9 — rebuilding them all, twice per render, cost most of the
## 28.8 ms a 16-player refresh took at 1 Hz; scratchpad pcb_probe).

const TEAM_RED: String = "red"
const TEAM_BLUE: String = "blue"
## Deathmatch: everyone in one table.
const TEAM_ALL: String = ""

const RED_TEAM_COLOR: Color = Color(0.937, 0.267, 0.267, 1.0)
const BLUE_TEAM_COLOR: Color = Color(0.231, 0.51, 0.965, 1.0)
## Deathmatch, and the colour the reference table is drawn in.
const NEUTRAL_COLOR: Color = Color(0.28, 0.88, 0.62, 1.0)

const ROW_SCENE: PackedScene = preload("res://scenes/battle/hud/scoreboard_row.tscn")

@onready var _team_label: Label = %TeamLabel
@onready var _score_label: Label = %ScoreLabel
@onready var _header: BattleScoreboardRow = %Header
@onready var _rows: VBoxContainer = %Rows

## "red" | "blue" | TEAM_ALL.
var _team: String = TEAM_ALL
## Roster entries currently rendered, already sorted.
var _players: Array = []
var _own_player_id: String = ""
## The round's team score ([method set_team_score]); -1 = not known, fall back to the kills sum.
var _team_score: int = -1
## The team whose look (panel style, width, caption colours) the caption carries now; a value no team has until the
## first [method _render_caption], so the look is applied once per team change instead of on every render.
var _caption_team: String = "?"


func _ready() -> void:
	_header.bind_header(team_color(_team))
	_render_caption()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_render_caption()


## Which team this table shows: [constant TEAM_RED], [constant TEAM_BLUE] or [constant TEAM_ALL].
func set_team(team: String) -> void:
	var wanted: String = team.strip_edges().to_lower()
	# The scoreboard names the team on every render; the same team again changes nothing on screen.
	if wanted == _team and is_node_ready():
		return
	_team = wanted
	if is_node_ready():
		_header.bind_header(team_color(_team))
		_rebuild_rows()
		_render_caption()


## The round's team score for this table (see the class comment); a negative value means none is known yet, and
## [method get_team_score] then sums the kills.
func set_team_score(score: int) -> void:
	if score == _team_score:
		return
	_team_score = score
	if is_node_ready():
		_render_caption()


## Replaces the rows with [param players] (roster entries), sorted by kills, then deaths, then name.
## The row whose `id` equals [param own_player_id] is highlighted.
func set_players(players: Array, own_player_id: String) -> void:
	_own_player_id = own_player_id
	_players = []
	for entry: Variant in players:
		if entry is Dictionary:
			_players.append(entry as Dictionary)
	_players.sort_custom(_compare_players)
	_rebuild_rows()
	_render_caption()


func get_player_count() -> int:
	return _players.size()


## The team's score: the round's own when the battle screen passed one, else the sum of the players' kills (see
## the class comment).
func get_team_score() -> int:
	if _team_score >= 0:
		return _team_score
	var total: int = 0
	for entry: Variant in _players:
		total += _read_int(entry as Dictionary, "kills")
	return total


## Colour of a table: the team's own, or the neutral green in deathmatch.
static func team_color(team: String) -> Color:
	match team:
		TEAM_RED:
			return RED_TEAM_COLOR
		TEAM_BLUE:
			return BLUE_TEAM_COLOR
		_:
			return NEUTRAL_COLOR


# --- Rendering ---------------------------------------------------------------------------------


func _rebuild_rows() -> void:
	# One row node per player, in order: the rows already there are re-bound, missing ones are added and the surplus
	# leaves the tree at once (as the full rebuild did) and is freed.
	var existing: Array[Node] = _rows.get_children()
	for surplus: int in range(existing.size() - 1, _players.size() - 1, -1):
		var child: Node = existing[surplus]
		_rows.remove_child(child)
		child.queue_free()
	var accent: Color = team_color(_team)
	var index: int = 0
	for entry: Variant in _players:
		var player: Dictionary = entry
		var row: BattleScoreboardRow = null
		if index < existing.size():
			row = existing[index] as BattleScoreboardRow
		else:
			row = ROW_SCENE.instantiate()
			_rows.add_child(row)
		row.bind(player, not _own_player_id.is_empty() and _read_string(player, "id") == _own_player_id,
			index, accent)
		index += 1


func _render_caption() -> void:
	var accent: Color = team_color(_team)
	if _caption_team != _team:
		_caption_team = _team
		add_theme_stylebox_override("panel", BattleResultStyle.make("BG", "GREEN" if _team.is_empty() else _team.to_upper(), 7))
		custom_minimum_size.x = 416 if _team.is_empty() else 466
		_team_label.add_theme_color_override("font_color", accent)
		_score_label.add_theme_color_override("font_color", accent)
	var caption: String = tr("BATTLE_SCORE_PLAYERS")
	match _team:
		TEAM_RED:
			caption = tr("MAP_TEAM_RED")
		TEAM_BLUE:
			caption = tr("MAP_TEAM_BLUE")
		_:
			pass
	_team_label.text = "%s (%d)" % [caption, _players.size()]
	# Deathmatch has no teams, so it has no team score either; the players' own kills are in the
	# Destroyed column of every row.
	_score_label.visible = false
	_score_label.text = str(get_team_score())


# --- Sorting -----------------------------------------------------------------------------------


## BATTLE_HUD_SPEC §2: "sorted by Destroyed, highest first". Fewer deaths breaks a tie, then the
## name, so equal rows keep a stable order instead of following the roster's arrival order.
static func _compare_players(left: Variant, right: Variant) -> bool:
	var a: Dictionary = left
	var b: Dictionary = right
	var kills_a: int = _read_int(a, "kills")
	var kills_b: int = _read_int(b, "kills")
	if kills_a != kills_b:
		return kills_a > kills_b
	var deaths_a: int = _read_int(a, "deaths")
	var deaths_b: int = _read_int(b, "deaths")
	if deaths_a != deaths_b:
		return deaths_a < deaths_b
	return _read_string(a, "username").naturalnocasecmp_to(_read_string(b, "username")) < 0


static func _read_string(source: Dictionary, key: String) -> String:
	var value: Variant = source.get(key)
	if value is String:
		return value as String
	return ""


## A roster number as int; a missing key, a null or text reads as 0 (JSON numbers arrive as float).
static func _read_int(source: Dictionary, key: String) -> int:
	var value: Variant = source.get(key)
	match typeof(value):
		TYPE_INT, TYPE_FLOAT:
			return int(value)
		_:
			return 0

